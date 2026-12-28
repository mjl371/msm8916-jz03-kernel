#!/usr/bin/env python3
"""Offline resolver regression tests; live resolution occurs separately in CI."""
import importlib.util
from pathlib import Path
import subprocess
import sys
sys.dont_write_bytecode = True
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("resolver", Path(__file__).with_name("resolve-kernel.py"))
r = importlib.util.module_from_spec(spec)
spec.loader.exec_module(r)


class ResolveTests(unittest.TestCase):
    def test_numeric_and_peeled(self):
        lines = "\n".join([
            f"{'a'*40}\trefs/tags/v7.4.9",
            f"{'b'*40}\trefs/tags/v7.4.11",
            f"{'c'*40}\trefs/tags/v7.4.11^{{}}",
            f"{'d'*40}\trefs/tags/v7.4.12-rc1",
            f"{'e'*40}\trefs/tags/v7.40.1",
            f"{'f'*40}\trefs/tags/v7.4.999-custom",
            f"{'1'*40}\trefs/tags/v7.4.01",
        ])
        with patch.object(subprocess, "check_output", return_value=lines):
            self.assertEqual(r.tags(r.STABLE, "7.4"), {9:"a"*40, 11:"c"*40})
            self.assertEqual(r.resolve("7.4")["version"], "7.4.11")
            self.assertEqual(r.resolve("7.4")["commit"], "c"*40)
            self.assertEqual(r.resolve("7.4.9")["version"], "7.4.9")

    def test_exact_no_fallback(self):
        with self.assertRaises(ValueError):
            r.resolve("6.18.9999", lambda *_: {})
        def timeout(*_):
            raise subprocess.TimeoutExpired("git", 120)
        with self.assertRaises(ValueError):
            r.resolve("6.18.71", timeout)
        self.assertTrue(r.resolve("6.18", timeout)["fallback"])

    def test_pin_and_alias(self):
        ver, repo, oid = r.FALLBACK["7.4"]
        self.assertEqual(r.resolve("7.4.0", lambda source, _: {0:oid} if source == r.MAINLINE else {}), dict(series="7.4",version=ver,repo=repo,commit=oid,fallback=False))
        with self.assertRaises(ValueError):
            r.resolve("7.4", lambda *_: {0:"a"*40,1:"b"*40})
        self.assertTrue(r.resolve("6.18", lambda *_: {70:"a"*40})["fallback"])

    def test_validation(self):
        for bad in ["7.5", "7.4-rc1", "7.4.01", "6.18.1;id", "--matrix", "v7.4"]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                r.resolve(bad, lambda *_: self.fail("lookup on invalid input"))


if __name__ == "__main__":
    unittest.main()
