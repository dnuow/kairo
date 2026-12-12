"""Exercise the optional signing path without using a certificate or network."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from tools.build_jams_peer import sign_windows


class SigningTest(unittest.TestCase):
    @patch("tools.build_jams_peer.subprocess.run")
    @patch("tools.build_jams_peer.platform.system", return_value="Windows")
    def test_signing_and_verification(self, platform, run):
        with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, {
                "ProgramFiles(x86)": tmp, "KAIRO_TIMESTAMP_URL": "https://example.invalid",
                "KAIRO_SIGN_THUMBPRINT": ""}):
            binary = Path(tmp)/"Test.exe"
            sign_windows(binary)
            run.assert_not_called()
            os.environ["KAIRO_SIGN_THUMBPRINT"] = "invalid"
            with self.assertRaises(ValueError):
                sign_windows(binary)
            os.environ["KAIRO_SIGN_THUMBPRINT"] = "A"*40
            with self.assertRaises(RuntimeError):
                sign_windows(binary)
            sdk = Path(tmp)/"Windows Kits/10/bin/10.0.1/x64"
            sdk.mkdir(parents=True)
            (sdk/"signtool.exe").touch()
            sign_windows(binary)
            self.assertEqual([call.args[0][1] for call in run.call_args_list], ["sign", "verify"])
            self.assertEqual(run.call_args_list[0].args[0].count("SHA256"), 2)
            self.assertTrue(all(call.kwargs["check"] for call in run.call_args_list))
            run.side_effect = [None, subprocess.CalledProcessError(1, "verify")]
            with self.assertRaises(subprocess.CalledProcessError):
                sign_windows(binary)
