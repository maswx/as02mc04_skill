#!/usr/bin/env python3
"""Serve captures, optionally running a fixed XDMA device for each same-origin POST."""
import argparse
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
from socketserver import ThreadingMixIn
from threading import Lock
import time
from urllib.parse import parse_qs

import fft


def read_request(body):
    fields = parse_qs(body.decode('ascii'), strict_parsing=True, keep_blank_values=True)
    if set(fields) != {'tone', 'amplitude'} or any(len(x) != 1 for x in fields.values()):
        raise ValueError('expected tone and amplitude')
    tone, amp = (float(fields[key][0]) for key in ('tone', 'amplitude'))
    if not 1 <= tone <= 511999 or not 0 <= amp <= 1:
        raise ValueError('out of range')
    return tone, amp


def check_channels(device, bdf):
    for direction in ('h2c', 'c2h'):
        path = Path('{}_{}_0'.format(device, direction))
        node = Path('/sys/class/xdma') / path.name
        if not path.is_char_device() or not node.exists() or node.resolve().parents[1].name != bdf:
            raise OSError('device does not match expected PCI address')


class Dashboard:
    def __init__(self, reports, device=None, bdf=None):
        self.device, self.bdf = device, bdf
        self.lock = Lock()
        self.ready = 0
        self.sequence = 0
        if device:
            check_channels(device, bdf)
        self.output = reports[0].parent / 'live'
        self.tones = []
        pages = []
        for path in reports:
            page = path.read_text(encoding='utf-8')
            data = json.loads(page.partition('const data = ')[2].partition(';\n')[0])
            if 'AS02MC04' not in page or not data.get('passed'):
                raise ValueError('expected a verified FFT report: ' + str(path))
            if device and (data.get('bdf') != bdf or data['source'] != 'xdma' or
                           data['fs'] != 1024000 or 'amplitude' not in data):
                raise ValueError('expected hardware captures for this device at 1.024 MS/s')
            self.tones.append(data['tone'] / 1000)
            pages.append(page)
        self.pages = {'/{}'.format(i or ''): self.decorate(page, i) for i, page in enumerate(pages)}
        self.pages['/index.html'] = self.pages['/']
        if device:
            self.pages['/live'] = self.pages['/']

    def decorate(self, page, selected=None):
        if self.device:
            page = page.replace('<form hidden ', '<form ', 1)
        if len(self.tones) > 1:
            links = ['<a href="/{}" {}>{:g} kHz</a>'.format(
                j or '', 'aria-current="page"' if selected == j else '', tone)
                for j, tone in enumerate(self.tones)]
            nav = '<nav aria-label="切换采集结果">已采集样例 {}</nav>'.format(''.join(links))
            page = page.replace('<section class="metrics"', nav + '\n<section class="metrics"', 1)
        return page.encode('utf-8')

    def capture(self, tone, amp, stream):
        if not self.lock.acquire(timeout=2):
            return None
        try:
            time.sleep(max(0, self.ready - time.monotonic()))
            self.ready = time.monotonic() + 0.05
            check_channels(self.device, self.bdf)
            frame = fft.run('xdma', None if stream else self.output,
                            tone=tone, amplitude=amp, device=self.device)
            self.sequence += 1
            if stream:
                frame['sequence'] = self.sequence
                return json.dumps(frame, allow_nan=False, separators=(',', ':')).encode('utf-8')
            return self.decorate((self.output / 'index.html').read_text(encoding='utf-8'))
        finally:
            self.lock.release()


class Server(ThreadingMixIn, HTTPServer):
    daemon_threads = True


class Report(BaseHTTPRequestHandler):
    timeout = 5

    def send_page(self, page, content_type="text/html"):
        self.send_response(200)
        self.send_header('Content-Type', content_type + '; charset=utf-8')
        self.send_header('Content-Length', str(len(page)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Frame-Options', 'DENY')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.end_headers()
        if self.command != 'HEAD':
            self.wfile.write(page)

    def do_GET(self):
        page = self.server.dashboard.pages.get(self.path.split('?', 1)[0])
        if page is None:
            return self.send_error(404)
        self.send_page(page)

    do_HEAD = do_GET

    def do_POST(self):
        dashboard = self.server.dashboard
        if self.path not in ('/run', '/frame') or not dashboard.device:
            return self.send_error(404)
        host = '{}:{}'.format(*self.server.server_address)
        if self.headers.get('Host') != host or self.headers.get('Origin') != 'http://' + host:
            return self.send_error(403)
        if self.headers.get_content_type() != 'application/x-www-form-urlencoded':
            return self.send_error(415)
        try:
            size = int(self.headers.get('Content-Length', '0'))
            if not 0 < size <= 128:
                return self.send_error(400)
            tone, amp = read_request(self.rfile.read(size))
        except ValueError:
            return self.send_error(400, 'Invalid frequency or amplitude')
        try:
            page = dashboard.capture(tone, amp, self.path == '/frame')
        except (OSError, ValueError) as exc:
            self.log_error('Capture failed: %s', exc)
            return self.send_error(503, 'FPGA capture failed')
        if page is None:
            return self.send_error(503, 'FPGA busy')
        self.send_page(page, 'application/json' if self.path == '/frame' else 'text/html')

    def log_request(self, code='-', size='-'):
        if getattr(self, 'path', None) != '/frame' or code != 200:
            super().log_request(code, size)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('report', type=Path, nargs='+')
    parser.add_argument('--bind', default='127.0.0.1')
    parser.add_argument('--port', type=int, default=8024)
    parser.add_argument('--device', help='enable live captures on this XDMA prefix')
    parser.add_argument('--bdf', help='expected domain:bus:slot.function')
    args = parser.parse_args()
    if bool(args.device) != bool(args.bdf):
        parser.error('live mode requires both --device and --bdf')
    dashboard = Dashboard(args.report, args.device, args.bdf)
    with Server((args.bind, args.port), Report) as server:
        server.dashboard = dashboard
        print('http://{}:{}/'.format(*server.server_address), flush=True)
        server.serve_forever()
