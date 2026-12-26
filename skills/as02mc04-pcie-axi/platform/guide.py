"""Read only selected workflow sections and bounded Vivado evidence offline."""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
FLOW = 'platform/development.md'
FIELD = 'field/README.md'
DFX = 'platform/quickstart.md'
SHELL = 'platform/README.md'
DFX_FLOW = 'platform/dfx-flow.md'
TANDEM = 'examples/pcie_fft/tandem/sequence.md'
FFT = 'examples/pcie_fft/README.md'
AXI = 'examples/pcie_axi/README.md'
# Use the same Markdown in an installed skill and in a standalone lab.
TOPICS = {
    'plan': (FLOW, '选择工程和交付边界'),
    'rtl': (FLOW, '设计接口与约束'),
    'sim': (FLOW, '仿真和参考模型'),
    'build': (FLOW, '综合与实现'),
    'signoff': (FLOW, '签核和时序收敛'),
    'deploy': (FLOW, '部署与验收'),
    'debug': (FLOW, '按现象定位故障'),
    'stage2': (FIELD, '选择 Stage 2 和导入基线'),
    'stage2-rtl': (FIELD, '实现用户逻辑'),
    'stage2-sim': (FIELD, '仿真用户 RTL'),
    'stage2-build': (FIELD, '构建与签核'),
    'stage2-load': (FIELD, '通过 MCAP 首次加载'),
    'stage2-test': (FIELD, '验证 AXI-Lite、DMA 和 MSI'),
    'stage2-debug': (FIELD, '按现象排查'),
    'dfx-flow': (DFX_FLOW, '选择 DFX 编译路径'),
    'dfx-base': (DFX_FLOW, '首次构建 DFX 静态平台'),
    'dfx-rm': (DFX_FLOW, '复用静态区编译 DFX 用户模块'),
    'dfx-check': (DFX_FLOW, 'DFX 签核、打包与在线加载'),
    'dfx': (DFX, '3. 先复现一个小 IP，再换成项目的 IP'),
    'status': (DFX, '2. 确认平台和 PCIe 通路'),
    'demo': (DFX, '预编译演示与恢复'),
    'load': (DFX, '4. 加载、检查和恢复'),
    'bar': (SHELL, 'BAR0 寄存器'),
    'shell': (SHELL, '仅在修改静态平台时全量重建'),
    'jtag': (SHELL, '首次加载完整镜像'),
    'recover': ('platform/host/README.md', '故障处理'),
    'axi': (AXI, '构建'),
    'axi-board': (AXI, '上板'),
    'stream': (FFT, '流格式和自检'),
    'fft': (FFT, '仿真和完整构建'),
    'tandem': (FFT, 'Tandem PCIe 两阶段部署'),
    'tandem-build': (TANDEM, '准备成对镜像'),
    'stage1': (TANDEM, '加载 Stage 1'),
    'mcap': (TANDEM, '枚举与检查 MCAP'),
    'fft-stage2': (TANDEM, '加载 FFT Stage 2'),
    'xdma': (TANDEM, '接管与实测'),
    'tandem-fault': (TANDEM, '异常处理与恢复'),
    'dma': (FFT, '实板运行'),
    'live': (FFT, '局域网演示'),
    'vpd': ('platform/golden.md', '主机身份'),
    'flash': ('platform/golden.md', 'Flash 流程'),
}


def guide(topic):
    if not topic:
        return '\n'.join('{:13} {}'.format(key, title) for key, (_, title) in TOPICS.items())
    name, title = TOPICS[topic]
    text = (ROOT / name).read_text(encoding='utf-8')
    heading = '## ' + title + '\n'
    before, marker, rest = text.partition('\n' + heading)
    if not marker:
        raise ValueError('Missing section in {}: {}'.format(name, title))
    return '{}:{}\n{}{}'.format(name, before.count('\n') + 2, heading,
                                  rest.split('\n## ', 1)[0].rstrip())


def report(directory):
    """Extract evidence only. Never infer that an image is safe to program."""
    if not directory.is_dir():
        raise ValueError('No such report directory: ' + str(directory))
    print('Evidence only / ' + str(directory))
    timing = directory / 'timing.rpt'
    if not timing.exists():
        timing = directory / 'timing_summary.rpt'
    for path in (timing, directory / 'route.rpt', directory / 'drc.rpt'):
        if not path.is_file():
            print('MISSING ' + ('timing.rpt or timing_summary.rpt' if path == timing else path.name))
            continue
        lines = path.read_text(errors='replace').splitlines()
        if path == timing:
            checks = {}
            for i, line in enumerate(lines):
                check = re.search(r'checking (\w+) \((\d+)\)', line)
                if check and (check[2] != '0' or check[1] in ('no_clock', 'unconstrained_internal_endpoints')):
                    checks[check[1]] = check[2]
                if line.strip().startswith('WNS(ns)') and 'WHS(ns)' in line:
                    print('\n'.join(lines[i:i+3]))
                    break
            else:
                print('UNKNOWN timing summary')
            print('check_timing: ' + (' '.join(k + '=' + v for k, v in checks.items()) or 'UNKNOWN'))
        elif path.name == 'route.rpt':
            for label in ('routable nets', 'fully routed nets', 'nets with routing errors'):
                print(next((line.strip() for line in lines if '# of ' + label in line), 'UNKNOWN ' + label))
        else:
            rows = [line for line in lines if re.search(r'\|\s*(Error|Critical Warning|Warning|Advisory)\s*\|', line)]
            print(next((line.strip() for line in lines if 'Checks found:' in line), 'UNKNOWN DRC summary'))
            for row in sorted(rows, key=lambda s: not re.search('Error|Critical Warning', s))[:10]:
                print(row[:180])
            if len(rows) > 10:
                print('More rules in ' + str(path))
    for name in ('ip', 'static', 'base', 'rm', 'module', 'images', 'synth', 'route', 'vivado', 'user', 'impl'):
        log = directory / (name + '.log')
        if log.is_file():
            with log.open(errors='replace') as stream:
                for number, line in enumerate(stream, 1):
                    if line.startswith(('ERROR:', 'CRITICAL WARNING:', 'ROUTE_PASS ', 'PR_VERIFY_PASS',
                                        'CAP_CHECK ', 'IMAGE_PASS ', 'IMPLEMENTATION_PASS ', 'BITSTREAM=')):
                        print('{}:{} {}'.format(log.name, number, line.strip()[:200]))
                        if line.startswith(('ERROR:', 'CRITICAL WARNING:')):
                            break
