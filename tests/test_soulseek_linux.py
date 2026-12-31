"""Test managed enrollment and credential reuse with disposable service fixtures."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import types
import unittest
from unittest.mock import Mock, patch


@unittest.skipUnless(os.name == 'posix', 'Linux Soulseek helper')
class LinuxSoulseek(unittest.TestCase):
    def setUp(self):
        self.entrypoint = Path(__file__).resolve().parents[1] / 'kairo-modules/system/assets/soulseek-linux.py'
        self.helper = types.ModuleType('soulseek_linux')
        exec(compile(self.entrypoint.read_bytes(), str(self.entrypoint), 'exec'), self.helper.__dict__)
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

    def test_slow_scan_and_login_have_separate_deadlines(self):
        process = Mock()
        process.poll.return_value = None
        # The scan takes almost three minutes. Login finishes 20 seconds later.
        with (patch.object(self.helper.time, 'monotonic', side_effect=[0, 5, 178, 178, 198]),
              patch.object(self.helper.time, 'sleep'),
              patch.object(self.helper, 'server_state', side_effect=[
                  None, {'isLoggedIn': False}, {'isLoggedIn': True}])):
            result = self.helper.wait_for_login(process, 13579, 'fixture', None)
        self.assertTrue(result['isLoggedIn'])

    def test_login_timeout_still_applies_after_api_responds(self):
        process = Mock()
        process.poll.return_value = None
        with (patch.object(self.helper.time, 'monotonic', side_effect=[0, 1, 1, 32]),
              patch.object(self.helper.time, 'sleep'),
              patch.object(self.helper, 'server_state', return_value={'isLoggedIn': False}),
              self.assertRaises(self.helper.StopSetup) as caught):
            self.helper.wait_for_login(process, 13579, 'fixture', None)
        self.assertEqual(caught.exception.code, self.helper.LOGIN_FAILED)

    def test_unresponsive_owned_backend_is_not_replaced(self):
        self.seed_sign_out()
        before = self.settings.read_bytes()
        with (patch.object(self.helper, 'owned_backend', return_value=42),
              patch.object(self.helper, 'server_state', return_value=None),
              patch.object(self.helper, 'start_backend') as start,
              self.assertRaises(self.helper.StopSetup) as caught):
            self.exercise(False)
        self.assertEqual(caught.exception.code, self.helper.API_UNAVAILABLE)
        start.assert_not_called()
        self.assertEqual(self.settings.read_bytes(), before)

    def test_sign_in_saves_keyring_and_cold_reopen_never_prompts(self):
        with (patch.object(self.helper, 'read_sign_in', return_value=('fixture-user', self.password)) as prompt,
              patch.object(self.helper, 'install_backend', return_value=self.root / 'slskd'),
              patch.object(self.helper, 'keyring', side_effect=[True, self.password]) as keyring,
              patch.object(self.helper, 'start_backend', return_value=Mock()) as start,
              patch.object(self.helper, 'server_state', return_value=None),
              patch.object(self.helper, 'wait_for_login', return_value={'username': 'fixture-user'})):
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
              patch.object(self.helper, 'wait_for_login', return_value={'username': 'fixture-user'})):
            self.exercise(True)
            self.assertFalse(self.creds.exists())
            decision.return_value = True
            self.exercise(True)
        self.assertEqual(json.loads(self.creds.read_text())['password'], self.password)
        self.assertEqual(self.creds.stat().st_mode & 0o777, 0o600)

    def seed_sign_out(self):
        self.creds.parent.mkdir()
        self.creds.write_text(json.dumps({'username': 'fixture-user'}))
        self.settings.write_text(json.dumps({'managed': 'linux', 'port': 13579, 'download_dir': '/default'}))
        (self.config / 'kairo-soulseek-key.txt').write_text('X-API-Key: disposable-fixture-key\n')

    def test_sign_out_checks_both_directions_before_disconnecting(self):
        self.seed_sign_out()
        active = [{'directories': [{'files': [{'state': 'InProgress'}]}]}]
        with (patch.object(self.helper, 'owned_backend', return_value=42),
              patch.object(self.helper, 'local_api', side_effect=[[], active]) as api,
              patch.object(self.helper.os, 'kill') as kill,
              self.assertRaises(self.helper.StopSetup) as caught):
            self.helper.connect(self.config, self.root, self.profile, False, self.helper.PROMPTS['en'], 'SignOut')
        self.assertEqual(caught.exception.code, self.helper.TRANSFERS_ACTIVE)
        self.assertEqual([call.args[2] for call in api.call_args_list], ['transfers/downloads', 'transfers/uploads'])
        kill.assert_not_called()
        self.assertTrue(self.creds.exists())
        self.assertNotIn('signed_out', json.loads(self.settings.read_text()))

    def test_sign_out_disconnects_and_forgets_credentials_without_reconnecting(self):
        self.seed_sign_out()
        options = {'directories': {'downloads': '/chosen-downloads'}}
        with (patch.object(self.helper, 'owned_backend', side_effect=[42, 42, None]),
              patch.object(self.helper, 'local_api', side_effect=[[], [], options, None]) as api,
              patch.object(self.helper.os, 'kill') as kill,
              patch.object(self.helper, 'keyring', return_value=True) as keyring):
            self.helper.connect(self.config, self.root, self.profile, False, self.helper.PROMPTS['en'], 'SignOut')
        api.assert_called_with(13579, 'disposable-fixture-key', 'server', b'"KAIRO signed out"', method='DELETE')
        kill.assert_called_once_with(42, self.helper.signal.SIGTERM)
        keyring.assert_called_once_with('clear', self.profile)
        self.assertFalse(self.creds.exists())
        self.assertEqual(json.loads(self.settings.read_text()),
                         {'managed': 'linux', 'port': 13579, 'download_dir': '/chosen-downloads', 'signed_out': True})
        with (patch.object(self.helper, 'server_state') as status,
              self.assertRaises(self.helper.StopSetup) as caught):
            self.exercise(False)
        status.assert_not_called()
        self.assertEqual(caught.exception.code, self.helper.SIGN_IN_REQUIRED)

    @unittest.skipUnless(os.getenv('KAIRO_TEST_REAL_SLSKD')=='1', 'real slskd download is opt-in')
    def test_sign_out_through_real_local_slskd(self):
        # Run the pinned backend offline so this test needs no account or peer.
        data=self.root/'xdg'
        root=data/'kairo/soulseek'
        profile=hashlib.sha256(os.fsencode(self.config.resolve())).hexdigest()
        directory=root/profile
        directory.mkdir(parents=True)
        downloads=self.root/'custom downloads'
        shared=self.root/'shared music'
        downloads.mkdir();shared.mkdir()
        track=downloads/'retained.flac'
        track.write_bytes(b'disposable local file')
        yaml=directory/'slskd.yml'
        yaml.write_text('directories:\n  downloads: '+json.dumps(str(downloads))+
                        '\nshares:\n  directories:\n    - '+json.dumps(str(shared))+'\n')
        credential=directory/'login.json'
        credential.write_text(json.dumps({'username':'fixture-user','password':self.password}))
        jobs=self.config/'kairo-soulseek-downloads.json'
        jobs.write_text('[{"title":"retained local transfer record"}]')
        port=self.helper.free_port()
        key='disposable-integration-api-key'
        self.settings.write_text(json.dumps({'managed':'linux','port':port,'download_dir':str(directory/'downloads')}))
        (self.config/'kairo-soulseek-key.txt').write_text('X-API-Key: '+key+'\n')
        binary=self.helper.install_backend(root)
        environment={name:value for name,value in os.environ.items() if not name.startswith('SLSKD_')}
        environment.update(XDG_DATA_HOME=str(data), SLSKD_API_KEY='cidr=127.0.0.1/32;'+key,
                           SLSKD_SLSK_LISTEN_PORT=str(self.helper.free_port()))
        log=self.root/'slskd.log'
        with log.open('wb') as output:
            daemon=subprocess.Popen([str(binary),'--app-dir',str(directory),'--http-ip-address','127.0.0.1',
                '--http-port',str(port),'--no-connect','--no-share-scan','--headless','--no-https','--no-version-check'],
                cwd=binary.parent,env=environment,stdout=output,stderr=subprocess.STDOUT,start_new_session=True)
        try:
            until=time.monotonic()+25
            while self.helper.server_state(port,key) is None:
                self.assertTrue(daemon.poll() is None and time.monotonic()<until,log.read_text(errors='replace'))
                time.sleep(.1)
            self.assertEqual(self.helper.owned_backend(root,directory,port),daemon.pid)
            preserved={p:p.read_bytes() for p in (track,yaml,jobs)}
            command=[sys.executable,str(self.entrypoint),'--config-dir',str(self.config),'--action']
            result=subprocess.run(command+['SignOut'],env=environment,capture_output=True,timeout=25)
            self.assertEqual(result.returncode,0,log.read_text(errors='replace'))
            daemon.wait(timeout=8)
            self.assertFalse(credential.exists())
            self.assertEqual(json.loads(self.settings.read_text()),
                             {'managed':'linux','port':port,'download_dir':str(downloads),'signed_out':True})
            self.assertEqual({p:p.read_bytes() for p in preserved},preserved)
            reopen=subprocess.run(command+['Start'],env=environment,capture_output=True,timeout=10)
            self.assertEqual(reopen.returncode,self.helper.SIGN_IN_REQUIRED)
            self.assertIsNone(self.helper.server_state(port,key))
        finally:
            if daemon.poll() is None:
                daemon.terminate()
                daemon.wait(timeout=8)
