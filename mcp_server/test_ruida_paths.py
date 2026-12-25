import json
import sys
import unittest
from types import SimpleNamespace
from unittest.mock import patch

from mcp_server import server
from mcp_server.server import ruida_send_paths

SQUARE_AND_CURVE = (
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
    '<rect x="10" y="10" width="40" height="40"/>'
    '<path d="M60 60 C 60 80 90 80 90 60"/>'
    "</svg>"
)


class FakeSerial:
    def __init__(self, *args, **kwargs):
        self.writes = []
        self.rts = False
        self.dtr = False

    def write(self, payload):
        self.writes.append(payload)

    def read(self, size):
        return b""

    def close(self):
        pass


class RuidaPathsTests(unittest.TestCase):
    def _no_serial(self):
        def boom(*args, **kwargs):
            raise AssertionError("serial must not be opened")
        return patch.dict(sys.modules, {"serial": SimpleNamespace(Serial=boom)})

    def test_dry_run_reports_stats_without_serial(self):
        with self._no_serial():
            result = json.loads(ruida_send_paths(svg=SQUARE_AND_CURVE, dry_run=True, width_mm=100, height_mm=100))
        self.assertEqual(result["status"], "dry_run")
        self.assertEqual(result["paths"], 2)
        self.assertFalse(result["auto_started"])
        x0, y0, x1, y1 = result["bbox_mm"]
        self.assertGreaterEqual(x0, 10.0)
        self.assertGreaterEqual(y0, 10.0)
        self.assertLessEqual(x1, 110.0 + 1e-6)
        self.assertLessEqual(y1, 110.0 + 1e-6)

    def test_rejects_bad_input_before_serial_access(self):
        cases = (
            {"svg": SQUARE_AND_CURVE, "power_pct": 61},
            {"svg": SQUARE_AND_CURVE, "speed_mm_s": 0},
            {"svg": SQUARE_AND_CURVE, "origin_x_mm": 1250, "width_mm": 100},   # off the bed
            {"svg": SQUARE_AND_CURVE, "origin_y_mm": 850, "height_mm": 100},   # off the bed
            {"svg": SQUARE_AND_CURVE, "width_mm": float("nan")},
            {"svg": SQUARE_AND_CURVE, "auto_start": "yes"},
            {"svg": SQUARE_AND_CURVE, "curve_steps": 1},
            {},                                                                 # neither svg nor paths
            {"svg": SQUARE_AND_CURVE, "paths": [[[0, 0], [1, 1]]]},             # both
            {"svg": '<svg xmlns="http://www.w3.org/2000/svg"><g transform="scale(2)"><path d="M0 0 L1 1"/></g></svg>'},
            {"svg": '<svg xmlns="http://www.w3.org/2000/svg"><path d="M0 0 A 5 5 0 0 1 10 0"/></svg>'},
            {"svg": '<!DOCTYPE svg [<!ENTITY x "y">]><svg xmlns="http://www.w3.org/2000/svg"/>'},
            {"svg": '<svg xmlns="http://www.w3.org/2000/svg"><text>hi</text></svg>'},   # nothing drawable
        )
        for args in cases:
            with self.subTest(args=str(args)[:80]), self._no_serial():
                result = json.loads(ruida_send_paths(**args))
                self.assertIn("error", result)

    def test_upload_does_not_start_and_payload_is_well_formed(self):
        serial_instance = FakeSerial()
        fake_serial_module = SimpleNamespace(Serial=lambda *a, **k: serial_instance)
        with patch.dict(sys.modules, {"serial": fake_serial_module}), patch("time.sleep"):
            result = json.loads(ruida_send_paths(svg=SQUARE_AND_CURVE, filename="TESTART"))
        self.assertFalse(result["auto_started"])
        self.assertEqual(len(serial_instance.writes), 1)

        raw = server._ruida_unswizzle(b"".join(serial_instance.writes), 0x11)
        self.assertEqual(raw[:2], b"\xD8\x12")      # file start
        self.assertEqual(raw[-1:], b"\xD7")         # end of file
        self.assertNotIn(b"\xD8\x00", raw)          # START_PROCESS never sent
        # Coordinates are 7-bit, so 0x88 / 0xA8 only occur as opcodes.
        moves, cuts = raw.count(b"\x88"), raw.count(b"\xA8")
        self.assertEqual(moves, 2 + 1)              # one move per path + final return-to-origin
        self.assertEqual(cuts, (5 - 1) + 16)        # rect: 4 cuts, curve: 16 flattened segments

    def test_auto_start_sends_start_process_only_when_asked(self):
        serial_instance = FakeSerial()
        fake_serial_module = SimpleNamespace(Serial=lambda *a, **k: serial_instance)
        with patch.dict(sys.modules, {"serial": fake_serial_module}), patch("time.sleep"):
            json.loads(ruida_send_paths(svg=SQUARE_AND_CURVE, auto_start=True))
        self.assertEqual(len(serial_instance.writes), 2)
        self.assertEqual(server._ruida_unswizzle(serial_instance.writes[1], 0x11), b"\xD8\x00")

    def test_polyline_input_and_ordering_cuts_travel(self):
        # Three collinear segments handed over out of order.
        paths = [[[100, 0], [110, 0]], [[0, 0], [10, 0]], [[50, 0], [60, 0]]]
        with self._no_serial():
            result = json.loads(ruida_send_paths(paths=paths, dry_run=True, width_mm=110, height_mm=10))
        self.assertEqual(result["paths"], 3)
        self.assertLess(result["travel_mm"], result["travel_mm_unoptimized"])

    def test_curve_flattening_hits_endpoints(self):
        polys = server._flatten_svg_path("M0 0 C 0 10 10 10 10 0", steps=16)
        self.assertEqual(len(polys), 1)
        self.assertEqual(len(polys[0]), 17)
        self.assertAlmostEqual(polys[0][-1][0], 10.0)
        self.assertAlmostEqual(polys[0][-1][1], 0.0)

    def test_relative_commands_and_close(self):
        polys = server._flatten_svg_path("m 10 10 h 5 v 5 h -5 z")
        self.assertEqual(polys[0][0], polys[0][-1])
        self.assertEqual(len(polys[0]), 5)


if __name__ == "__main__":
    unittest.main()
