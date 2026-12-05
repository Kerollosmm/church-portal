import json
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from top_libs import aggregate_top_libs, format_report


class TopLibsTest(unittest.TestCase):
    def test_aggregates_library_and_package_sizes_and_sorts_descending(self):
        info = {
            "elements": {
                "library": {
                    "l1": {"name": "package:foo/a.dart", "size": 12000},
                    "l2": {"name": "package:foo/b.dart", "size": 8000},
                    "l3": {"name": "package:bar/c.dart", "size": 50000},
                    "l4": {"name": "dart:core", "size": 15000},
                    "l5": {"name": "church_portal/main.dart", "size": 4000},
                    "l6": {
                        "name": "<unnamed>",
                        "canonicalUri": "package:flutter/src/widgets/text.dart",
                        "size": 16000,
                    },
                    "l7": {
                        "name": "<unnamed>",
                        "canonicalUri": "file:///C:/repo/lib/ui/home.dart",
                        "size": 6000,
                    },
                }
            },
            "program": {"size": 100000},
        }
        with tempfile.TemporaryDirectory() as tmp:
            p = pathlib.Path(tmp) / "main.dart.js.info.json"
            p.write_text(json.dumps(info), encoding="utf-8")
            result = aggregate_top_libs(p, limit=25)

        self.assertEqual(result["total_program_bytes"], 100000)
        packages = result["packages"]
        self.assertEqual(packages[0], ("package:bar", 50000, 1))
        self.assertEqual(packages[1], ("package:foo", 20000, 2))
        self.assertEqual(packages[2], ("package:flutter", 16000, 1))
        self.assertEqual(packages[3], ("dart:core", 15000, 1))
        self.assertIn(("app", 6000, 1), packages)
        self.assertIn(("church_portal", 4000, 1), packages)
        libs = result["libraries"]
        self.assertEqual(libs[0], ("package:bar/c.dart", 50000))
        self.assertIn(("app:lib/ui/home.dart", 6000), libs)
        report = format_report(result, limit=25)
        self.assertIn("package:bar", report)
        self.assertIn("50,000", report)

    def test_handles_list_elements_zero_size_dart_tool_limit_and_missing_file(self):
        from top_libs import main

        info = {
            "elements": {
                "library": [
                    {"name": "<unnamed>", "canonicalUri": "file:///repo/.dart_tool/gen.dart", "size": 2500},
                    {"name": "zero", "size": 0},
                    {"name": "package:a/a.dart", "size": 9000},
                    {"name": "package:b/b.dart", "size": 5000},
                ]
            },
            "program": {"size": 0},
        }
        with tempfile.TemporaryDirectory() as tmp:
            p = pathlib.Path(tmp) / "info.json"
            p.write_text(json.dumps(info), encoding="utf-8")
            result = aggregate_top_libs(p, limit=2)
            all_libs = aggregate_top_libs(p, limit=10)["libraries"]
            missing_rc = main(["top_libs.py", str(pathlib.Path(tmp) / "missing.json")])

        self.assertEqual(missing_rc, 1)
        self.assertEqual(len(result["packages"]), 2)
        self.assertEqual(len(result["libraries"]), 2)
        self.assertEqual(result["total_library_bytes"], 16500)
        self.assertNotIn("zero", [n for n, _ in all_libs])
        self.assertIn(("app:.dart_tool/gen.dart", 2500), all_libs)


if __name__ == "__main__":
    unittest.main()
