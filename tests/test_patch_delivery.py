"""Exercise Sync verification independently of a full installer build."""
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import build_release as builder
import verify_release as verifier


class PatchDelivery(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.app = {"scripts/kairo.lua": b"loader", builder.BUILD_INFO: json.dumps({
            "schema": 1, "version": "1", "modified": False, "revision": "abc"}).encode()}
        (self.root / "scripts").mkdir()
        (self.root / "scripts/kairo.lua").write_bytes(b"loader")

    def pack(self, app):
        data = builder.make_patch(app, "1", 0)
        (self.root / verifier.PATCH).write_bytes(data)
        record = {"artifacts": {verifier.PATCH: {"bytes": len(data), "sha256": builder.sha256(data)}},
                  "payload": {k: builder.sha256(v) for k, v in self.app.items()},
                  "application_files": len(self.app), "application_bytes": sum(map(len, self.app.values())),
                  "version": "1", "source_revision": "abc", "dirty_qa_build": False}
        (self.root / "build-record.json").write_text(json.dumps(record))

    def test_live_and_recorded_sources(self):
        self.pack(self.app)
        verifier.verify(self.root, self.root)
        (self.root / "scripts/kairo.lua").write_bytes(b"edited")
        with self.assertRaisesRegex(ValueError, "Source differs"):
            verifier.verify(self.root, self.root)
        verifier.verify(self.root, self.root, snapshot_only=True)
        self.pack({**self.app, "scripts/kairo.lua": b"edited"})
        with self.assertRaisesRegex(ValueError, "inventory"):
            verifier.verify(self.root, self.root, snapshot_only=True)

    def test_reject_outside_path(self):
        self.pack({**self.app, builder.MODULE_ROOT + "/../other": b""})
        with self.assertRaisesRegex(ValueError, "Unexpected patch entry"):
            verifier.verify(self.root, self.root)
