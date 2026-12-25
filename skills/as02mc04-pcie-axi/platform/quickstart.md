# 从已有平台开始验证 IP

已安装对应 golden 的板卡可以直接跑预编译示例。开发新 IP 时只编译用户分区。
本流程针对 AS02MC04 / XCKU3P-FFVB676-2-E，一块板卡同一时刻只运行一个用户模块。

| 目标 | 需要的环境 |
|---|---|
| 校验文件、创建工作区 | Linux、Python 3.6+ 标准库、约 60 MiB 空间 |
| 通过 PCIe 测试现成镜像 | 小端 x86 Linux、可访问 BAR0 的 PCI sysfs、空闲且未绑定驱动的目标端点 |
| 仿真和独立编译 IP | Bash、XSim、Vivado 2025.2 及 Kintex UltraScale+ 器件支持 |
| 首次向 SRAM 下载平台 | 已核实的 FT232H 线缆和 Vivado Hardware Manager |

## 1. 在其他项目里创建工作区

在含 `SKILL.md` 的目录执行，或从其他项目用绝对路径运行该目录的 `lab.py`。
把目标目录改为项目中尚未创建的子目录。已有工作区直接进入并运行 verify。

```bash
python3 lab.py init ../ip-lab
cd ../ip-lab
python3 lab.py verify
```

`init` 不操作硬件，不需要 sudo。它把硬件文件放到 `build/dfx`，复制开发工具并创建
可编辑的 `ip/`。安装目录内的原件不变。verify 检查文件哈希、平台 ID、用户清单和 BIT/MCS 数据。
本版平台 ID 为 `5235e39cf089552118136f4cf1566fe2`。如果只想离线验证，直接转到第 3 节。

## 2. 确认平台和 PCIe 通路

以下命令使用同一 Bash 会话。核实插槽、BDF 及驱动占用。如果没有运行 golden，
先参照[平台部署](README.md)将工作区 `build/dfx/add/boot.bit` 下载至 SRAM。
原厂固件、其他项目和本包的独立 AXI 样例使用不同的寄存器协议。不要向未知设备写寄存器。

```bash
lspci -Dnn
read -rp "FPGA BDF: " BDF
lspci -nnk -s "$BDF"
dev=(--bdf "$BDF")
# 仅针对已确认的 VMware 直通旧映射 dabc:1017，取消下一行注释
# dev+=(--allow-legacy-id)
sudo python3 lab.py status "${dev[@]}"
```

正常 ID 为 `10ee:a004`。看到 `link`、`icap_available` 为 true，且 `isolated`、
`busy`、`error` 为 false 时可进行下一步。刚上电时 `done` 可为 false。
平台 ID 不匹配时停止加载并找到匹配的完整镜像和静态检查点。

## 预编译演示与恢复

沿用上一节核验后的 Bash 数组 `dev`。开始切换前停止其他访问。以下命令会重置用户区，要求当前为 ADD，成功后回到 ADD。
运行期间保持原 PCIe 映射，检查链路、字数、模块 ID 和算术结果。

```bash
sudo python3 lab.py demo "${dev[@]}"
```

预期看到 `PASS: 2 live PCIe partial loads, ADD restored`。仅测试寄存器时可改用
`sudo python3 platform/host/dfx.py selftest "${dev[@]}"`，支持 ADD、XOR、SUB。

### 免编译体验乘法器

初始化时已经带有经过实板验证的 `mul`。板卡空闲且确认可重置用户逻辑时，依次运行以下命令。
每条命令成功后再继续。该测试使用随包的原始 MUL1 主机脚本，请在改写 `ip/check.py` 之前执行。

```bash
sudo python3 lab.py load mul "${dev[@]}"
sudo python3 ip/check.py "${dev[@]}"
sudo python3 lab.py load add "${dev[@]}"
```

预计返回 39 组向量通过和 `operands_restored` 为 true。切回 ADD 会重新初始化其状态。
如果只需确认已有环境可用，到这里即可结束。若出现隔离、错误或超时，按[故障处理](host/README.md)操作。

## 3. 先复现一个小 IP，再换成项目的 IP

Vivado 的实际编译顺序、检查点用途与局部镜像签核见 [DFX 编译流程](dfx-flow.md)。
工作区默认示例是 32 位无符号乘法，返回低 32 位。输入、部分积、求和分三级流水。
可在没有硬件的编译机上运行，仿真与综合读取同一份 RTL。
`lab.py build` 编译工作区的 `ip/rtl` 时，还会用 `ip/tb.sv` 检查综合后功能网表。
仿真失败会在布局前停止，完整输出保留在本次模块目录中。

```bash
bash ip/sim.sh
python3 lab.py build mul_v1 0x4d554c31
```

如果需要单独重放综合后仿真，可执行以下命令。

```bash
bash ip/sim.sh build/dfx/mul_v1/user_funcsim.v
```

先运行 `python3 lab.py report build/dfx/mul_v1`，再按需查看该目录下的 `module.log`、`timing.rpt`、`route.rpt` 和 `drc.rpt`。
检查 `ROUTE_PASS`、`PR_VERIFY_PASS`、`IMAGE_PASS` 和最终清单。检查点复用会跳过 XDMA
综合及静态区重新布局。重复编译使用 `mul_v2` 等新目录名，保留可用版本。

| 工作区文件 | 换成项目 IP 时的修改点 |
|---|---|
| `ip/rtl/multiply_ip.sv` | 换成被测 RTL。默认构建只读取该目录顶层 .sv 和 .v，按文件名排序 |
| `ip/rtl/user_top.sv` | 保留端口，接入新 IP，映射参数、输入、结果和状态，为模块分配独立的 32 位 ID |
| `ip/tb.sv` | 修改仿真向量、延迟和参考值。保持顶层 tb、成功输出 PASS、异常用 $fatal |
| `ip/check.py` | 修改 MODULE_ID、寄存器操作和预期输出。自检前核对 ID，测试完成后恢复能恢复的寄存器 |

用户区在 BAR0 的 `0x100..0x4fc`，32 位对齐。主机地址减去 `0x100` 得到 RTL 字节地址。
模板中 `0x100` 是只读 ID，`0x104/108` 为两个操作数，`0x10c` 为结果。
写入操作数后 3 个 250 MHz 时钟更新结果。多周期或可变延迟 IP 应提供 start、busy、done
和超时检查。分区读口使用组合读出，耗时计算应放在寄存器之前。详见[接口和地址表](README.md)。

已有独立 RTL 目录时可使用 `python3 lab.py build myip_v1 0x49503031 --rtl /path/to/rtl`。
它必须包含兼容的 `user_top`，命令中的 ID 必须与 RTL 返回值一致。使用外部 RTL 目录时工具会跳过模板网表仿真，应自行运行对应项目的仿真和主机检查。
使用相同的板卡和分区接口时保留静态平台。其他时钟、.xci 或额外约束需另行集成。

## 4. 加载、检查和恢复

先按第 2 节确认平台和空闲状态，沿用同一 Bash 会话的 `dev`。下面的命令对应未修改的乘法器模板。使用自定义 IP 时替换名称和测试程序。
若编译机与上板机分开，在上板机初始化同版工作区，再复制同目录的 `模块名.json` 和
`模块名.bin` 到对应的 `build/dfx/模块名/`，同步受信任的自检脚本。只加载可信的构建输出。

```bash
sudo python3 lab.py load mul_v1 "${dev[@]}"
sudo python3 ip/check.py "${dev[@]}"
sudo python3 lab.py load add "${dev[@]}"
sudo python3 platform/host/dfx.py selftest "${dev[@]}"
```

预期乘法器自检报告 39 组向量和 `operands_restored`。最后两条在测试结束时切回 ADD 并验证。
若发生错误，先保存 `lab.py status` 和日志，按[故障处理](host/README.md)操作。
VPD、PCIe 配置和 Flash 操作参见[产品信息和持久启动](golden.md)。
