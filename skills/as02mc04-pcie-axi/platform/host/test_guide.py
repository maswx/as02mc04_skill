"""Offline checks for workflow lookup and bounded evidence extraction."""
from contextlib import redirect_stdout
import importlib.util
import io
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('guide', str(Path(__file__).resolve().parents[1] / 'guide.py'))
guide = importlib.util.module_from_spec(spec)
spec.loader.exec_module(guide)


class GuideTests(unittest.TestCase):
    def test_every_topic_resolves_to_one_section(self):
        for key, (name, _) in guide.TOPICS.items():
            with self.subTest(topic=key):
                location, section = guide.guide(key).split('\n', 1)
                path, number = location.rsplit(':', 1)
                self.assertEqual(path, name)
                source = (guide.ROOT / name).read_text(encoding='utf-8').splitlines()
                begin = int(number) - 1
                end = next((i for i in range(begin + 1, len(source))
                            if source[i].startswith('## ')), len(source))
                self.assertEqual(section, '\n'.join(source[begin:end]).rstrip())
                self.assertGreater(len(section.splitlines()), 1)

    def test_incomplete_run_with_negative_slack_and_diagnostics(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            (path / 'timing_summary.rpt').write_text(
                '1. checking no_clock (2)\n WNS(ns) WHS(ns)\n ------- -------\n -0.125 0.032\n')
            (path / 'route.rpt').write_text('# of nets with routing errors.... : 7 :\n')
            (path / 'drc.rpt').write_text(
                'Checks found: 13\n' + '| MEM | Warning | RAM | 1 |\n' * 12 + '| CLK | Error | clocks | 1 |\n')
            (path / 'module.log').write_text('starting\nERROR: first issue\nERROR: second issue\n')
            buffer = io.StringIO()
            with redirect_stdout(buffer):
                guide.report(path)
            result = buffer.getvalue()
            for value in ('-0.125', 'no_clock=2', '7 :', '| CLK | Error', 'module.log:2 ERROR: first issue'):
                self.assertIn(value, result)
            self.assertNotIn('second issue', result)
            self.assertNotIn('PASS', result)
            self.assertLess(result.count('| MEM |'), 10)

    def test_missing_evidence_is_visible(self):
        with tempfile.TemporaryDirectory() as tmp:
            buffer = io.StringIO()
            with redirect_stdout(buffer):
                guide.report(Path(tmp))
            self.assertEqual(buffer.getvalue().count('MISSING'), 3)
