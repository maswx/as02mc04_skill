# masw VPD 与板载 golden 启动镜像

这是一个完整的 DFX 静态平台，首次启动包含 ADD。它从 SPI NOR 地址 0 直接配置，
不包含 Tandem PCIe 或自动回退控制器。保留原第二镜像不代表可以自动回退。
全部路径以[初始化后的工作区](quickstart.md)为基准。[实板记录](golden-validation.md)列出实测边界。

## 主机身份

| 字段 | 内容 |
|---|---|
| PCI ID | `10ee:a004` |
| PCI capability | PF0 0x70 → 0xB0，ID 0x03，VPD 数据寄存器 0xB4 |
| Product Name | masw FPGA Accelerator |
| PN | MASW-KU3P-001 |
| SN | MASW00000001 |
| MN | masw |
| V0 | 1.0.0 |

SN 是此示例的产品序列号，与 FT232H 线缆序列号无关。多板部署应分配各自的 SN。
标准 VPD 使用[只读 ROM](rtl/masw_vpd.sv)，更新字段时同时更新长度、RV 校验和及测试。
Vivado 2025.2 的单 PF XDMA 没有开放 legacy 选项。构建脚本启用 `cfg_ext_if`，
在链接后设置 KU3P 硬核的 legacy 接口及 next pointer，生成镜像前再次核查。
参见 [AMD PG213 配置空间](https://docs.amd.com/r/en-US/pg213-pcie4-ultrascale-plus/Configuration-Space)。

在真实 PCI 配置空间可见时，检查以下结果。使用实际 BDF，并确认目标没有绑定驱动且 BAR0 已启用。

```bash
printf 'FPGA BDF: '
read -r BDF
sudo lspci -vv -nn -s "$BDF"
sudo python3 platform/host/dfx.py vpd --native --bdf "$BDF"
```

原生路径读取 Linux PCI sysfs 的 `vpd` 文件。只显示芯片名和设备编号的普通 `lspci` 首行
来自主机数据库。如需本机查表显示名称，可以临时运行
`lspci -i platform/masw.ids -nn -s "$BDF"`。该文件只针对本项目的 `10ee:a004`，
不应覆盖系统数据库。它也无法改变 VMware 缓存的旧 ID。

```bash
sudo python3 platform/host/dfx.py vpd --bdf "$BDF"
```

该命令从 BAR0 的 0x40 至 0x8c 读取同一 ROM。输出标记为 `BAR0 mirror`。
仅在已确认 VMware 显示旧 ID `dabc:1017` 时添加 `--allow-legacy-id`。

若 VMware 沿用旧能力链、Linux 没有生成 `vpd` 文件，且已确认运行本版平台，
可在停止其他配置访问后直接读取 PCI 配置空间。

```bash
sudo python3 platform/host/dfx.py vpd --direct --bdf "$BDF" --allow-legacy-id
```

工具检查平台签名和 0xB0 的 VPD 能力头。它只向 0xB2 的地址寄存器提交读请求
（F=0），等待 F=1 后取 0xB4 数据并验证 RV 校验和。它不修改 VPD 内容。
输出 `PCI config VPD (0xb0)` 表示寄存器可读。系统自动发现能力链需另用
`lspci -vv` 和 `--native` 验证。存在 Linux `vpd` 节点时禁用直接访问。

## 构建与验证

使用预置文件时先运行 `python3 lab.py verify` 和 `python3 platform/host/test_golden.py`。
若自行[全量重建](README.md)，检查时序、DRC、静态兼容性以及 `add/images.log` 的四项 `VPD_CHECK`，
下文所有路径均应换为本次构建的输出目录。
`build/dfx/add/boot.bit` 和 `build/dfx/add/golden.mcs` 来自同一完整设计。
JTAG SRAM 验证使用前者，持久写入使用后者。切勿烧写用户局部镜像。
切换静态版本的同时更换 `shell.id`、检查点、用户清单和局部二进制。

## Flash 流程

本脚本针对单片 Micron MT25QU256 兼容的 32 MiB SPI NOR、Master SPI 绑带 001、
四线 SPI、32 位地址，以及 KU3P IDCODE 04A63093。原镜像应使用相同的配置格式。
脚本要求本机 Vivado 2025.2、Linux 的 Python 3、cmp、sha256sum、可访问的
FT232H 及独占的 Hardware Manager 连接。不要在未核实的其他板卡上套用。
在维护窗口中执行并保持供电。首次启动速度、冷启动 BIOS 枚举和断电恢复需分别测试。

1. 按平台说明核对 BDF、板卡、线缆及驱动。为本次操作准备新的私有备份目录，
   使用 `inspect` 保存设备快照，并在使用 JTAG 替换 FPGA SRAM 前 `remove`。
   包括备份在内的间接 Flash 操作都需要先下载临时 SPI 桥，期间 PCIe 不可用。

```bash
umask 077
printf 'FT232H serial: '
read -r serial
mkdir -p "$HOME/fpga-backups"
backup=$(mktemp -d "$HOME/fpga-backups/ku3p.XXXXXXXX")
printf 'Backup directory: %s\n' "$backup"
flash=platform/tcl/flash.tcl
mcs=build/dfx/add/golden.mcs
vivado -mode batch -source "$flash" -tclargs backup "$serial" "$backup"
(cd "$backup" && sha256sum original.bin original2.bin > backup.sha256)
python3 platform/host/golden.py "$mcs" "$backup/original.bin" "$backup/original2.bin"
```

2. 检查日志的 JEDEC 字节为 `20 bb 19`，两份备份均为 33,554,432 字节且完全一致。
   将完整备份和 SHA-256 保存到持久私有目录。用平台说明中的完整 SRAM 下载流程
   加载 `boot.bit`，重新扫描并核对平台 ID、VPD、ADD 自检和用户模块切换。
   写入前再次保存快照、停止访问并移除端点。

3. 仅在明确授权更新启动 Flash 时执行下列写入。脚本将检查 MCS 的校验和、地址连续性、
   前 16 MiB 限制、启动镜像和原备份，并比对当前卡的第一个扇区。
   `use_file` 限定擦写范围。写入后执行 Vivado 校验并读回全片，比较写入数据和
   从 MCS 末尾到 Flash 末端的全部原始字节，包含最后一个扇区的剩余部分。
   不得忽略失败或自动重试擦除。

```bash
vivado -mode batch -source "$flash" -tclargs write "$serial" "$backup" "$mcs"
```

4. 确认校验通过后单独从 Flash 重载，检查 DONE 和 EOS，重扫原上游桥，
   比较读回平台 ID 与 `build/dfx/shell.id`，复测 VPD 和用户模块。

```bash
vivado -mode batch -source "$flash" -tclargs boot "$serial" "$backup"
```

若失败，保留日志、原镜像和当前读回。可用已知可用的完整 bit 文件临时恢复 SRAM。
恢复原 Flash 是另一次持久写入，需核对目标和原始备份的哈希与地址范围。
不要把备份加入公开发布包。
