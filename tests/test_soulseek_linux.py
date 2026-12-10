"""Test managed enrollment and credential reuse with disposable service fixtures."""
import json
import os
from pathlib import Path
import tempfile
import types
import unittest
from unittest.mock import Mock, patch


@unittest.skipUnless(os.name == 'posix', 'Linux Soulseek helper')
class LinuxSoulseek(unittest.TestCase):
    def setUp(self):
        file = Path(__file__).resolve().parents[1] / 'kairo-modules/system/assets/soulseek-linux.py'
        self.helper = types.ModuleType('soulseek_linux')
        exec(compile(file.read_bytes(), str(file), 'exec'), self.helper.__dict__)
        temp = tempfile.TemporaryDirectory(prefix='kairo-soulseek-linux-')
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name) / 'data'
        self.config = Path(temp.name) / 'mpv'
        self.config.mkdir()
        self.root.mkdir()
        self.profile = 'fixture-profile'
        self.creds = self.root / self.profile / 'login.json'
        self.settings = self.config / 'kairo-soulseek.json'
        self.password = 'disposable-fixture-password'

    def exercise(self, sign_in):
        self.helper.connect(self.config, self.root, self.profile, sign_in, self.helper.PROMPTS['en'])

    def test_sign_in_saves_keyring_and_cold_reopen_never_prompts(self):
        with (patch.object(self.helper, 'read_sign_in', return_value=('fixture-user', self.password)) as prompt,
              patch.object(self.helper, 'install_backend', return_value=self.root / 'slskd'),
              patch.object(self.helper, 'keyring', side_effect=[True, self.password]) as keyring,
              patch.object(self.helper, 'start_backend', return_value=Mock()) as start,
              patch.object(self.helper, 'server_state', return_value=None),
              patch.object(self.helper, 'wait_for_login')):
            self.exercise(True)
            settings = self.settings.read_bytes()
            self.assertEqual(json.loads(settings)['managed'], 'linux')
            self.assertEqual(json.loads(self.creds.read_text()), {'username': 'fixture-user'})
            self.exercise(False)
        self.assertEqual(prompt.call_count, 1)
        self.assertEqual(start.call_count, 2)
        self.assertEqual(start.call_args_list[0].args[:-1], start.call_args_list[1].args[:-1])
        self.assertEqual(keyring.call_args_list[1].args, ('lookup', self.profile))
        self.assertEqual(self.settings.read_bytes(), settings)
        self.assertEqual(self.creds.stat().st_mode & 0o777, 0o600)

    def test_failed_sign_in_terminates_the_failed_instance_and_writes_no_credentials(self):
        error = self.helper.StopSetup(self.helper.LOGIN_FAILED)
        process = Mock()
        process.poll.return_value = None
        with (patch.object(self.helper, 'read_sign_in', return_value=('fixture-user', self.password)),
              patch.object(self.helper, 'install_backend', return_value=self.root / 'slskd'),
              patch.object(self.helper, 'start_backend', return_value=process),
              patch.object(self.helper, 'wait_for_login', side_effect=error),
              self.assertRaises(self.helper.StopSetup) as caught):
            self.exercise(True)
        self.assertEqual(caught.exception.code, self.helper.LOGIN_FAILED)
        process.terminate.assert_called_once()
        self.assertFalse(self.creds.exists())
        self.assertFalse(self.settings.exists())

    def test_private_storage_requires_confirmation(self):
        with (patch.object(self.helper, 'read_sign_in', return_value=('fixture-user', self.password)),
              patch.object(self.helper, 'install_backend', return_value=self.root / 'slskd'),
              patch.object(self.helper, 'keyring', return_value=None),
              patch.object(self.helper, 'offer_private_storage', return_value=False) as decision,
              patch.object(self.helper, 'start_backend', return_value=Mock()),
              patch.object(self.helper, 'wait_for_login')):
            self.exercise(True)
            self.assertFalse(self.creds.exists())
            decision.return_value = True
            self.exercise(True)
        self.assertEqual(json.loads(self.creds.read_text())['password'], self.password)
        self.assertEqual(self.creds.stat().st_mode & 0o777, 0o600)
